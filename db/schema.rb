# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.0].define(version: 2026_12_23_090000) do
  create_schema "heroku_ext"

  # These are extensions that must be enabled in order to support this database
  enable_extension "heroku_ext.pg_stat_statements"
  enable_extension "pg_catalog.plpgsql"

  create_table "distillator_acquisition_executions", force: :cascade do |t|
    t.bigint "refresh_cycle_id"
    t.bigint "original_cycle_id", null: false
    t.string "repository", null: false
    t.bigint "workflow_id", null: false
    t.string "ref", null: false
    t.string "status", null: false
    t.bigint "run_id"
    t.integer "run_attempt"
    t.string "remote_status"
    t.string "remote_conclusion"
    t.string "head_sha"
    t.datetime "observed_at"
    t.bigint "acquisition_receipt_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["acquisition_receipt_id"], name: "acquisition_execution_receipt_idx"
    t.index ["original_cycle_id"], name: "unique_acquisition_cycle_dispatch", unique: true
    t.index ["refresh_cycle_id"], name: "index_distillator_acquisition_executions_on_refresh_cycle_id"
    t.index ["repository", "run_id"], name: "unique_acquisition_remote_run", unique: true
  end

  create_table "distillator_acquisition_receipts", force: :cascade do |t|
    t.bigint "refresh_cycle_id"
    t.bigint "original_cycle_id", null: false
    t.string "provider", null: false
    t.string "execution_id", null: false
    t.jsonb "result_evidence", null: false
    t.datetime "payload_verified_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["original_cycle_id", "provider", "execution_id"], name: "unique_acquisition_execution", unique: true
    t.index ["refresh_cycle_id"], name: "index_distillator_acquisition_receipts_on_refresh_cycle_id"
  end

  create_table "distillator_fetch_attempts", force: :cascade do |t|
    t.bigint "profile_id", null: false
    t.bigint "website_id"
    t.string "token", null: false
    t.string "mode", null: false
    t.string "status", default: "running", null: false
    t.string "outcome"
    t.integer "http_status"
    t.float "duration_ms"
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profile_id"], name: "index_distillator_fetch_attempts_on_profile_id"
    t.index ["token"], name: "index_distillator_fetch_attempts_on_token", unique: true
  end

  create_table "distillator_fetch_caches", force: :cascade do |t|
    t.string "uri_key", null: false
    t.string "normalized_url"
    t.text "html"
    t.text "body"
    t.string "name"
    t.jsonb "json_ld"
    t.datetime "scrape_date"
    t.datetime "successful_refresh"
    t.integer "http_response_code"
    t.jsonb "headers", default: {}, null: false
    t.jsonb "signals", default: {}, null: false
    t.jsonb "hints", default: [], null: false
    t.string "final_url"
    t.jsonb "redirect_chain", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "health_status"
    t.string "health_severity"
    t.jsonb "health_reasons", default: [], null: false
    t.integer "html_bytes", default: 0, null: false
    t.integer "body_bytes", default: 0, null: false
    t.boolean "redirected", default: false, null: false
    t.string "network_status"
    t.string "content_type"
    t.jsonb "hint_keys", default: [], null: false
    t.string "primary_issue_key"
    t.string "primary_issue_error_code"
    t.string "primary_issue_label"
    t.string "primary_issue_severity"
    t.string "primary_issue_category"
    t.jsonb "issue_keys", default: [], null: false
    t.jsonb "issue_hints", default: [], null: false
    t.boolean "delete_candidate", default: false, null: false
    t.index ["content_type"], name: "index_distillator_fetch_caches_on_content_type"
    t.index ["delete_candidate"], name: "index_distillator_fetch_caches_on_delete_candidate"
    t.index ["health_severity"], name: "index_distillator_fetch_caches_on_health_severity"
    t.index ["health_status"], name: "index_distillator_fetch_caches_on_health_status"
    t.index ["hints"], name: "index_distillator_fetch_caches_on_hints", using: :gin
    t.index ["http_response_code"], name: "index_distillator_fetch_caches_on_http_response_code"
    t.index ["issue_hints"], name: "index_distillator_fetch_caches_on_issue_hints", using: :gin
    t.index ["issue_keys"], name: "index_distillator_fetch_caches_on_issue_keys", using: :gin
    t.index ["network_status"], name: "index_distillator_fetch_caches_on_network_status"
    t.index ["normalized_url"], name: "index_distillator_fetch_caches_on_normalized_url"
    t.index ["primary_issue_category"], name: "index_distillator_fetch_caches_on_primary_issue_category"
    t.index ["primary_issue_key"], name: "index_distillator_fetch_caches_on_primary_issue_key"
    t.index ["primary_issue_severity"], name: "index_distillator_fetch_caches_on_primary_issue_severity"
    t.index ["redirect_chain"], name: "index_distillator_fetch_caches_on_redirect_chain", using: :gin
    t.index ["redirected"], name: "index_distillator_fetch_caches_on_redirected"
    t.index ["scrape_date"], name: "index_distillator_fetch_caches_on_scrape_date"
    t.index ["signals"], name: "index_distillator_fetch_caches_on_signals", using: :gin
    t.index ["successful_refresh"], name: "index_distillator_fetch_caches_on_successful_refresh"
    t.index ["updated_at"], name: "index_distillator_fetch_caches_on_updated_at"
    t.index ["uri_key"], name: "index_distillator_fetch_caches_on_uri_key", unique: true
  end

  create_table "distillator_fetch_deferred_jobs", force: :cascade do |t|
    t.bigint "profile_id"
    t.string "active_job_id", null: false
    t.string "job_class", null: false
    t.string "status", null: false
    t.string "reason", null: false
    t.jsonb "job_payload", default: {}, null: false
    t.datetime "retry_at"
    t.integer "deferrals", default: 0, null: false
    t.integer "failed_fetches", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "unique_fetch_deferred_job", unique: true
  end

  create_table "distillator_fetch_host_profiles", force: :cascade do |t|
    t.string "host", null: false
    t.string "mode", default: "inherit", null: false
    t.integer "delay_ms", default: 5000, null: false
    t.integer "min_delay_ms", default: 1000, null: false
    t.integer "max_delay_ms", default: 60000, null: false
    t.float "latency_ema_ms"
    t.integer "success_streak", default: 0, null: false
    t.integer "failure_streak", default: 0, null: false
    t.bigint "requests_count", default: 0, null: false
    t.datetime "next_request_at"
    t.datetime "cooldown_until"
    t.datetime "suspended_at"
    t.string "suspension_reason"
    t.datetime "last_increase_at"
    t.datetime "last_request_at"
    t.datetime "last_enforced_at"
    t.datetime "last_throttled_at"
    t.string "last_outcome"
    t.integer "last_status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["host"], name: "index_distillator_fetch_host_profiles_on_host", unique: true
  end

  create_table "distillator_fetch_host_sites", force: :cascade do |t|
    t.bigint "profile_id", null: false
    t.bigint "website_id", null: false
    t.bigint "requests_count", default: 0, null: false
    t.string "last_outcome"
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["profile_id", "website_id"], name: "unique_fetch_host_site", unique: true
    t.index ["profile_id"], name: "index_distillator_fetch_host_sites_on_profile_id"
    t.index ["website_id"], name: "index_distillator_fetch_host_sites_on_website_id"
  end

  create_table "distillator_fetch_pacing_receipts", force: :cascade do |t|
    t.string "active_job_id", null: false
    t.string "kind", null: false
    t.integer "position", null: false
    t.string "request_digest", null: false
    t.jsonb "payload", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id", "kind", "position"], name: "unique_fetch_pacing_receipt", unique: true
  end

  create_table "distillator_migration_baselines", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.bigint "validation_run_id", null: false
    t.jsonb "validation_run_ids", null: false
    t.datetime "validated_at", null: false
    t.string "configuration_digest", null: false
    t.string "configuration_fingerprint", null: false
    t.jsonb "page_fingerprints", null: false
    t.integer "eligible_pages", null: false
    t.integer "thorough_passes", null: false
    t.string "backend", null: false
    t.datetime "created_at", null: false
    t.index ["website_id", "validated_at", "validation_run_id"], name: "distillator_migration_baseline_history"
    t.index ["website_id", "validation_run_id"], name: "unique_distillator_migration_validation", unique: true
  end

  create_table "distillator_publications", force: :cascade do |t|
    t.bigint "website_id"
    t.bigint "refresh_cycle_id"
    t.string "artifact", null: false
    t.string "version", null: false
    t.string "dataset_uri", null: false
    t.string "download_url", null: false
    t.string "sha256", null: false
    t.bigint "byte_size", null: false
    t.integer "eligible_event_count", null: false
    t.integer "conversion_exclusion_count", null: false
    t.integer "emitted_event_node_count", null: false
    t.jsonb "local_outcomes", default: {}, null: false
    t.datetime "stored_at"
    t.datetime "submission_attempted_at"
    t.datetime "submission_accepted_at"
    t.integer "submission_http_code"
    t.datetime "registration_confirmed_at"
    t.datetime "manifest_stored_at"
    t.string "manifest_error"
    t.string "failure_stage"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["artifact", "version"], name: "index_distillator_publications_on_artifact_and_version", unique: true
    t.index ["dataset_uri"], name: "index_distillator_publications_on_dataset_uri", unique: true
    t.index ["refresh_cycle_id"], name: "index_distillator_publications_on_refresh_cycle_id"
    t.index ["website_id"], name: "index_distillator_publications_on_website_id"
    t.index ["website_id", "created_at", "id"], name: "publication_website_history"
  end

  create_table "distillator_refresh_cycles", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "status", default: "building", null: false
    t.text "root_url", null: false
    t.text "error_message"
    t.datetime "completed_at"
    t.datetime "queue_completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "publication_authorization", default: {}, null: false
    t.string "operation_kind", default: "publish", null: false
    t.string "refresh_stage"
    t.index ["website_id"], name: "index_distillator_refresh_cycles_on_website_id"
    t.index ["website_id"], name: "one_open_refresh_cycle", unique: true, where: "((status)::text = ANY ((ARRAY['building'::character varying, 'running'::character varying, 'blocked'::character varying, 'ready'::character varying, 'exporting'::character varying, 'failed'::character varying])::text[]))"
  end

  create_table "distillator_refresh_tasks", force: :cascade do |t|
    t.bigint "cycle_id", null: false
    t.string "active_job_id", null: false
    t.string "job_class", null: false
    t.string "status", default: "queued", null: false
    t.jsonb "job_payload", default: {}, null: false
    t.text "error_message"
    t.datetime "retry_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "unique_distillator_refresh_task", unique: true
    t.index ["cycle_id"], name: "index_distillator_refresh_tasks_on_cycle_id"
  end

  create_table "distillator_rollout_events", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "from_mode"
    t.string "to_mode", null: false
    t.string "actor"
    t.string "reason"
    t.jsonb "readiness_snapshot", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["to_mode"], name: "index_distillator_rollout_events_on_to_mode"
    t.index ["website_id", "created_at"], name: "index_distillator_rollout_events_on_website_id_and_created_at"
    t.index ["website_id"], name: "index_distillator_rollout_events_on_website_id"
  end

  create_table "distillator_site_transitions", force: :cascade do |t|
    t.bigint "batch_id", null: false
    t.bigint "website_id"
    t.bigint "pre_run_id"
    t.bigint "post_run_id"
    t.string "website_name", null: false
    t.string "seedurl"
    t.integer "position", null: false
    t.string "status", default: "queued", null: false
    t.string "phase", default: "queued", null: false
    t.string "initial_mode", null: false
    t.string "expected_mode", null: false
    t.bigint "expected_event_id"
    t.string "phase_token"
    t.datetime "started_at"
    t.datetime "phase_started_at"
    t.datetime "deadline_at"
    t.datetime "completed_at"
    t.string "final_mode"
    t.string "final_backend"
    t.text "reason"
    t.jsonb "phase_results", default: {}, null: false
    t.integer "estimated_seconds"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "cancel_requested_at"
    t.index ["batch_id", "position"], name: "index_distillator_site_transitions_on_batch_id_and_position", unique: true
    t.index ["batch_id"], name: "index_distillator_site_transitions_on_batch_id"
    t.index ["post_run_id"], name: "index_distillator_site_transitions_on_post_run_id"
    t.index ["pre_run_id"], name: "index_distillator_site_transitions_on_pre_run_id"
    t.index ["website_id"], name: "index_distillator_site_transitions_on_website_id"
    t.index ["website_id"], name: "one_active_site_transition", unique: true, where: "((status)::text = ANY (ARRAY[('queued'::character varying)::text, ('running'::character varying)::text]))"
  end

  create_table "distillator_transition_batches", force: :cascade do |t|
    t.string "request_key", null: false
    t.string "selection_context"
    t.datetime "stopped_at"
    t.jsonb "check_options", default: {"strictness" => "strict", "sample_mode" => "all"}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "last_reconciled_at"
    t.string "workflow_action", default: "validate", null: false
    t.index ["request_key"], name: "index_distillator_transition_batches_on_request_key", unique: true
  end

  create_table "distillator_transition_checkpoints", force: :cascade do |t|
    t.bigint "transition_run_id", null: false
    t.integer "offset", null: false
    t.integer "page_count", null: false
    t.jsonb "payload", null: false
    t.index ["transition_run_id", "offset"], name: "index_transition_checkpoints_on_run_and_offset", unique: true
  end

  create_table "distillator_transition_evidence", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "url", null: false
    t.string "cohort_key"
    t.string "check_kind", null: false
    t.string "status", null: false
    t.integer "statement_delta"
    t.boolean "statement_count_delta_acceptable"
    t.boolean "export_diff_checked"
    t.string "export_diff_status"
    t.boolean "export_diff_accepted"
    t.integer "rdf_added_count"
    t.integer "rdf_removed_count"
    t.string "wringer_uri_key"
    t.string "distillator_uri_key"
    t.integer "wringer_http_code"
    t.integer "distillator_http_code"
    t.string "primary_issue_key"
    t.jsonb "details", default: {}, null: false
    t.datetime "checked_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "transition_run_id"
    t.index ["check_kind"], name: "index_distillator_transition_evidence_on_check_kind"
    t.index ["checked_at"], name: "index_distillator_transition_evidence_on_checked_at"
    t.index ["cohort_key"], name: "index_distillator_transition_evidence_on_cohort_key"
    t.index ["status"], name: "index_distillator_transition_evidence_on_status"
    t.index ["transition_run_id"], name: "index_distillator_transition_evidence_on_transition_run_id"
    t.index ["website_id", "check_kind", "checked_at"], name: "index_transition_evidence_on_site_kind_checked_at"
    t.index ["website_id", "url", "check_kind", "checked_at"], name: "index_transition_evidence_on_site_url_kind_checked_at"
    t.index ["website_id"], name: "index_distillator_transition_evidence_on_website_id"
  end

  create_table "distillator_transition_exclusions", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.bigint "source_run_id", null: false
    t.text "url", null: false
    t.text "reason", null: false
    t.jsonb "recorded_evidence", default: {}, null: false
    t.datetime "revoked_at"
    t.text "revocation_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_run_id"], name: "index_distillator_transition_exclusions_on_source_run_id"
    t.index ["website_id", "url"], name: "idx_transition_exclusions_active_url", unique: true, where: "(revoked_at IS NULL)"
    t.index ["website_id"], name: "index_distillator_transition_exclusions_on_website_id"
  end

  create_table "distillator_transition_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "status", default: "queued", null: false
    t.string "configuration_digest", null: false
    t.datetime "requested_at", null: false
    t.datetime "started_at"
    t.datetime "completed_at"
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "check_options", default: {}, null: false
    t.jsonb "progress", default: {}, null: false
    t.index ["website_id"], name: "index_distillator_transition_runs_on_website_id"
    t.index ["website_id"], name: "one_active_transition_run_per_website", unique: true, where: "((status)::text = ANY (ARRAY[('queued'::character varying)::text, ('running'::character varying)::text]))"
  end

  create_table "distillator_virtual_document_bodies", force: :cascade do |t|
    t.bigint "collection_id", null: false
    t.string "sha256", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["collection_id", "sha256"], name: "virtual_bodies_collection_hash", unique: true
  end

  create_table "distillator_virtual_document_collections", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.bigint "resource_list_id", null: false
    t.string "source_url", null: false
    t.string "id_key", default: "id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "scheduled_single_array", default: false, null: false
    t.string "canonical_head_template"
    t.string "canonical_path_prefix"
    t.index ["resource_list_id"], name: "virtual_collections_root", unique: true
    t.index ["website_id"], name: "virtual_collections_website"
  end

  create_table "distillator_virtual_document_generations", force: :cascade do |t|
    t.bigint "collection_id", null: false
    t.string "attempt_key", null: false
    t.string "projection_revision", null: false
    t.string "raw_sha256", null: false
    t.string "collection_sha256", null: false
    t.datetime "verified_at", null: false
    t.jsonb "manifest", null: false
    t.jsonb "inventory_changes", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["collection_id", "attempt_key"], name: "virtual_generations_attempt", unique: true
    t.index ["collection_id", "id"], name: "virtual_generations_latest"
  end

  create_table "distillator_virtual_event_identities", force: :cascade do |t|
    t.bigint "collection_id", null: false
    t.bigint "website_id", null: false
    t.bigint "webpage_id"
    t.bigint "legacy_webpage_id"
    t.string "record_id", null: false
    t.string "canonical_url"
    t.string "rdf_uri"
    t.string "resolution_method"
    t.datetime "resolved_at"
    t.datetime "activated_at"
    t.datetime "last_attempt_at"
    t.string "last_issue"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "canonical_url"], name: "virtual_event_identity_canonical"
    t.index ["website_id", "rdf_uri"], name: "virtual_event_identity_rdf", unique: true
    t.index ["collection_id", "record_id"], name: "virtual_event_identity_record", unique: true
    t.index ["legacy_webpage_id"], name: "virtual_identity_legacy_webpage"
    t.index ["webpage_id"], name: "virtual_identity_webpage"
  end

  create_table "dsl_library_entries", force: :cascade do |t|
    t.string "name", null: false
    t.text "body", null: false
    t.text "description"
    t.integer "revision", default: 1, null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "aliases", default: [], null: false
    t.index ["name"], name: "index_dsl_library_entries_on_name", unique: true
  end

  create_table "dsl_library_versions", force: :cascade do |t|
    t.bigint "dsl_library_entry_id", null: false
    t.integer "revision", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name"
    t.index ["dsl_library_entry_id", "revision"], name: "idx_on_dsl_library_entry_id_revision_97b85997d0", unique: true
    t.index ["dsl_library_entry_id"], name: "index_dsl_library_versions_on_dsl_library_entry_id"
  end

  create_table "entity_external_identifiers", force: :cascade do |t|
    t.string "provider", null: false
    t.string "value", null: false
    t.string "resource_uri", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "value"], name: "index_entity_external_identifiers_on_provider_and_value", unique: true
    t.index ["resource_uri"], name: "index_entity_external_identifiers_on_resource_uri"
  end

  create_table "entity_review_operations", force: :cascade do |t|
    t.uuid "request_key", null: false
    t.string "kind", null: false
    t.string "input_digest", null: false
    t.bigint "website_id"
    t.bigint "statement_id"
    t.string "resource_uri"
    t.jsonb "before_state", default: {}, null: false
    t.jsonb "after_state", default: {}, null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["request_key"], name: "index_entity_review_operations_on_request_key", unique: true
    t.index ["statement_id"], name: "index_entity_review_operations_on_statement_id"
    t.index ["website_id"], name: "index_entity_review_operations_on_website_id"
  end

  create_table "event_lifecycle_decisions", force: :cascade do |t|
    t.bigint "event_lifecycle_run_id", null: false
    t.bigint "webpage_id"
    t.bigint "original_webpage_id", null: false
    t.string "url", null: false
    t.string "language", null: false
    t.string "rdf_uri", null: false
    t.string "outcome", null: false
    t.string "reason", null: false
    t.jsonb "evidence", default: {}, null: false
    t.datetime "prior_archive_date"
    t.datetime "new_archive_date"
    t.boolean "applied", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_lifecycle_run_id", "original_webpage_id"], name: "one_event_lifecycle_decision_per_run_page", unique: true
    t.index ["event_lifecycle_run_id"], name: "index_event_lifecycle_decisions_on_event_lifecycle_run_id"
    t.index ["webpage_id"], name: "index_event_lifecycle_decisions_on_webpage_id"
    t.check_constraint "outcome::text = ANY (ARRAY['excluded'::character varying, 'retained'::character varying, 'held'::character varying, 'unavailable'::character varying]::text[])", name: "event_lifecycle_decision_outcome"
  end

  create_table "event_lifecycle_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "kind", default: "stored_pages", null: false
    t.string "mode", null: false
    t.string "status", default: "queued", null: false
    t.string "configuration_digest", null: false
    t.datetime "reference_time", null: false
    t.jsonb "inputs", default: {}, null: false
    t.jsonb "counts", default: {}, null: false
    t.integer "cursor", default: 0, null: false
    t.integer "batch", default: 0, null: false
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "last_progress_at"
    t.datetime "next_batch_at"
    t.string "job_id"
    t.string "error_code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id"], name: "index_event_lifecycle_runs_on_website_id"
    t.index ["website_id"], name: "one_active_stored_event_lifecycle_run", unique: true, where: "(((kind)::text = 'stored_pages'::text) AND ((status)::text = ANY ((ARRAY['queued'::character varying, 'running'::character varying, 'waiting'::character varying, 'enqueue_failed'::character varying])::text[])))"
    t.check_constraint "mode::text = ANY (ARRAY['dry_run'::character varying, 'apply'::character varying]::text[])", name: "event_lifecycle_run_mode"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying, 'running'::character varying, 'waiting'::character varying, 'completed'::character varying, 'failed'::character varying, 'stale'::character varying, 'enqueue_failed'::character varying, 'batch_limit'::character varying, 'no_progress'::character varying]::text[])", name: "event_lifecycle_run_status"
  end

  create_table "event_review_assessments", force: :cascade do |t|
    t.bigint "website_id"
    t.bigint "statement_id"
    t.uuid "request_key", null: false
    t.string "input_digest", null: false
    t.string "verdict", null: false
    t.string "reviewer", null: false
    t.text "note", null: false
    t.text "reference"
    t.string "capture_assessment", null: false
    t.string "evidence_version", null: false
    t.jsonb "evidence", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["request_key", "statement_id"], name: "index_event_reviews_on_request_and_statement", unique: true
    t.index ["statement_id"], name: "index_event_review_assessments_on_statement_id"
    t.index ["website_id"], name: "index_event_review_assessments_on_website_id"
  end

  create_table "health_baselines", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.datetime "captured_at", null: false
    t.datetime "completed_at", null: false
    t.string "configuration_digest", null: false
    t.integer "payload_version", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id"], name: "index_health_baselines_on_website_id", unique: true
  end

  create_table "health_diagnostic_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.bigint "webpage_id"
    t.string "status", default: "queued", null: false
    t.string "configuration_digest", null: false
    t.jsonb "options", default: {}, null: false
    t.jsonb "result", default: {}, null: false
    t.string "error_code"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "website_id, COALESCE(webpage_id, (0)::bigint)", name: "one_active_health_diagnostic_per_scope", unique: true, where: "((status)::text = ANY ((ARRAY['queued'::character varying, 'running'::character varying])::text[]))"
    t.index ["webpage_id"], name: "index_health_diagnostic_runs_on_webpage_id"
    t.index ["website_id"], name: "index_health_diagnostic_runs_on_website_id"
  end

  create_table "health_portfolio_report_items", force: :cascade do |t|
    t.bigint "health_portfolio_report_id", null: false
    t.bigint "website_id", null: false
    t.string "website_name", null: false
    t.string "seedurl", null: false
    t.boolean "client", null: false
    t.string "status", default: "queued", null: false
    t.string "configuration_digest"
    t.string "error_code"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.jsonb "summary", default: {}, null: false
    t.jsonb "result", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "business_importance"
    t.index ["health_portfolio_report_id", "website_id"], name: "index_health_portfolio_items_on_report_and_website", unique: true
    t.check_constraint "business_importance >= 0 AND business_importance <= 99", name: "health_portfolio_item_business_importance_range"
  end

  create_table "health_portfolio_reports", force: :cascade do |t|
    t.string "cohort", null: false
    t.string "status", default: "queued", null: false
    t.string "dispatch_error"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cohort", "id"], name: "index_health_portfolio_reports_on_cohort_and_id"
    t.index ["cohort"], name: "one_active_health_portfolio_per_cohort", unique: true, where: "((status)::text = ANY ((ARRAY['queued'::character varying, 'running'::character varying])::text[]))"
  end

  create_table "health_priority_adjustments", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "finding_key", null: false
    t.integer "adjustment", null: false
    t.datetime "expires_at"
    t.string "reason", limit: 255
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "finding_key"], name: "idx_health_priority_adjustments_identity", unique: true
    t.check_constraint "adjustment = ANY (ARRAY['-1'::integer, 1])", name: "health_priority_adjustment_one_level"
  end

  create_table "health_ranking_audits", force: :cascade do |t|
    t.date "scheduled_on"
    t.datetime "captured_at", null: false
    t.string "status", null: false
    t.string "source_revision"
    t.integer "duration_ms", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["scheduled_on"], name: "index_health_ranking_audits_on_scheduled_on", unique: true
  end

  create_table "health_source_checkpoints", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.datetime "captured_at", null: false
    t.integer "payload_version", null: false
    t.string "configuration_digest", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "id"], name: "index_health_source_checkpoints_on_website_id_and_id"
  end

  create_table "jsonld_outputs", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.json "frame"
  end

  create_table "messages", force: :cascade do |t|
    t.string "message"
    t.string "artifact"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.bigint "publication_id"
    t.index ["publication_id"], name: "index_messages_on_publication_id"
  end

  create_table "monitoring_issues", force: :cascade do |t|
    t.string "fingerprint", null: false
    t.string "seedurl", null: false
    t.string "website_name"
    t.text "url"
    t.bigint "source_id"
    t.bigint "statement_id"
    t.string "property_name"
    t.text "message", null: false
    t.integer "occurrences", default: 1, null: false
    t.datetime "first_seen_at", null: false
    t.datetime "last_seen_at", null: false
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind", default: "dsl_error", null: false
    t.bigint "preprocessing_policy_id"
    t.bigint "webpage_id"
    t.jsonb "evidence", default: {}, null: false
    t.index ["fingerprint"], name: "index_monitoring_issues_on_fingerprint", unique: true
    t.index ["kind", "webpage_id"], name: "index_monitoring_issues_on_kind_and_webpage_id"
    t.index ["last_seen_at"], name: "index_monitoring_issues_on_last_seen_at"
    t.index ["preprocessing_policy_id", "kind"], name: "index_monitoring_issues_on_preprocessing_policy_id_and_kind"
    t.index ["seedurl", "resolved_at"], name: "index_monitoring_issues_on_seedurl_and_resolved_at"
  end

  create_table "monitoring_weekly_reports", force: :cascade do |t|
    t.date "week_on", null: false
    t.datetime "captured_at", null: false
    t.jsonb "observations", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["week_on"], name: "index_monitoring_weekly_reports_on_week_on", unique: true
  end

  create_table "monitoring_settings", force: :cascade do |t|
    t.string "mailbox"
    t.date "last_digest_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "weekly_pulse_enabled", default: true, null: false
    t.integer "maintenance_threshold", default: 10, null: false
    t.boolean "maintenance_notifications_enabled", default: false, null: false
    t.date "last_maintenance_mail_on"
    t.jsonb "maintenance_state", default: {}, null: false
    t.date "last_pulse_week_on"
    t.check_constraint "id = 1", name: "monitoring_settings_singleton"
  end

  create_table "pairing_review_decisions", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "en_url", limit: 2048, null: false
    t.string "fr_url", limit: 2048
    t.string "action", limit: 16, null: false
    t.string "reviewer", limit: 120, null: false
    t.text "note"
    t.string "inventory_digest", limit: 64
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "id"], name: "index_pairing_reviews_on_website_and_id"
    t.index ["website_id"], name: "index_pairing_review_decisions_on_website_id"
    t.check_constraint "action::text = 'pair'::text AND fr_url IS NOT NULL OR action::text <> 'pair'::text AND fr_url IS NULL", name: "pairing_review_counterpart_required_for_pair"
    t.check_constraint "action::text = ANY (ARRAY['pair'::character varying::text, 'unpair'::character varying::text, 'automatic'::character varying::text])", name: "pairing_review_action_allowed"
  end

  create_table "pairing_verification_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "snapshot_digest", limit: 64, null: false
    t.string "status", limit: 24, null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "id"], name: "index_pairing_verification_runs_latest"
    t.index ["website_id"], name: "index_pairing_verification_runs_on_website_id"
    t.check_constraint "status::text = ANY (ARRAY['verified'::character varying::text, 'blocked'::character varying::text, 'inconclusive'::character varying::text])", name: "pairing_verification_run_status_allowed"
  end

  create_table "preprocessing_policies", force: :cascade do |t|
    t.bigint "statement_id", null: false
    t.bigint "website_id", null: false
    t.bigint "webpage_id", null: false
    t.bigint "source_id", null: false
    t.string "seedurl", null: false
    t.boolean "enabled", default: false, null: false
    t.boolean "inputs_verified", default: false, null: false
    t.boolean "monitoring_enabled", default: true, null: false
    t.integer "interval_hours", default: 12, null: false
    t.integer "stale_after_hours", default: 48, null: false
    t.jsonb "input_statement_ids", default: [], null: false
    t.datetime "next_due_at"
    t.bigint "active_run_id"
    t.datetime "lease_expires_at"
    t.datetime "last_enqueued_at"
    t.datetime "last_attempt_at"
    t.datetime "last_success_at"
    t.datetime "last_checked_at"
    t.string "last_result"
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["enabled", "next_due_at"], name: "index_preprocessing_policies_on_enabled_and_next_due_at"
    t.index ["statement_id"], name: "index_preprocessing_policies_on_statement_id", unique: true
  end

  create_table "preprocessing_runs", force: :cascade do |t|
    t.bigint "preprocessing_policy_id", null: false
    t.string "status", null: false
    t.string "configuration_digest", null: false
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "output_refreshed_at"
    t.jsonb "input_observations", default: [], null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "activity_context", default: {}, null: false
    t.index ["preprocessing_policy_id"], name: "index_preprocessing_runs_on_preprocessing_policy_id"
  end

  create_table "properties", force: :cascade do |t|
    t.string "label"
    t.string "value_datatype"
    t.string "uri"
    t.bigint "rdfs_class_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "expected_class"
    t.index ["rdfs_class_id"], name: "index_properties_on_rdfs_class_id"
  end

  create_table "rdfs_classes", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "resource_list_date_evidences", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.text "url", null: false
    t.string "language", null: false
    t.string "configuration_digest", null: false
    t.string "status", null: false
    t.jsonb "dates", default: [], null: false
    t.jsonb "evidence", default: {}, null: false
    t.datetime "checked_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "url", "language"], name: "unique_resource_list_date_evidence", unique: true
    t.index ["website_id"], name: "index_resource_list_date_evidences_on_website_id"
  end

  create_table "resource_list_historical_checks", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.bigint "webpage_id", null: false
    t.string "configuration_digest", null: false
    t.string "status", null: false
    t.datetime "checked_at", null: false
    t.jsonb "evidence", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["webpage_id"], name: "index_resource_list_historical_checks_on_webpage_id"
    t.index ["website_id", "webpage_id"], name: "unique_resource_list_historical_check", unique: true
    t.index ["website_id"], name: "index_resource_list_historical_checks_on_website_id"
  end

  create_table "resource_list_exclusions", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.text "url", null: false
    t.string "language", null: false
    t.string "reason", default: "past_event", null: false
    t.string "configuration_digest", null: false
    t.jsonb "evidence", default: {}, null: false
    t.datetime "checked_at", null: false
    t.datetime "retry_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "url"], name: "index_resource_list_exclusions_on_website_id_and_url", unique: true
    t.index ["website_id"], name: "index_resource_list_exclusions_on_website_id"
  end

  create_table "resource_list_monitoring_states", force: :cascade do |t|
    t.bigint "webpage_id", null: false
    t.bigint "website_id", null: false
    t.datetime "scheduled_at"
    t.datetime "verified_at"
    t.datetime "probed_at"
    t.datetime "completed_at"
    t.string "contents_digest"
    t.jsonb "listed_urls", default: [], null: false
    t.jsonb "absent_archived_urls", default: [], null: false
    t.jsonb "pending_probe_urls", default: [], null: false
    t.integer "reappearances", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["webpage_id"], name: "index_resource_list_monitoring_states_on_webpage_id", unique: true
    t.index ["website_id"], name: "index_resource_list_monitoring_states_on_website_id"
  end

  create_table "resource_list_refresh_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "status", default: "running", null: false
    t.jsonb "details", default: {}, null: false
    t.text "error_message"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id"], name: "index_resource_list_refresh_runs_on_website_id"
  end

  create_table "resource_list_test_runs", force: :cascade do |t|
    t.bigint "website_id", null: false
    t.string "status", default: "queued", null: false
    t.jsonb "details", default: {}, null: false
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["website_id", "id"], name: "index_resource_list_test_runs_latest"
    t.index ["website_id"], name: "index_resource_list_test_runs_on_website_id"
  end

  create_table "search_exceptions", force: :cascade do |t|
    t.string "name"
    t.bigint "rdfs_class_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "uri"
    t.index ["rdfs_class_id"], name: "index_search_exceptions_on_rdfs_class_id"
  end

  create_table "sources", force: :cascade do |t|
    t.string "algorithm_value"
    t.boolean "selected"
    t.string "selected_by"
    t.string "language"
    t.boolean "render_js"
    t.bigint "property_id"
    t.bigint "website_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "label"
    t.boolean "auto_review", default: false
    t.index ["property_id"], name: "index_sources_on_property_id"
    t.index ["website_id"], name: "index_sources_on_website_id"
  end

  create_table "statements", force: :cascade do |t|
    t.string "cache"
    t.string "status"
    t.string "status_origin"
    t.datetime "cache_refreshed", precision: nil
    t.datetime "cache_changed", precision: nil
    t.bigint "source_id"
    t.bigint "webpage_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.boolean "selected_individual", default: false
    t.boolean "manual", default: false
    t.jsonb "fetch_provenance", default: {}, null: false
    t.index ["source_id", "webpage_id"], name: "index_statements_on_source_id_and_webpage_id", unique: true
    t.index ["source_id"], name: "index_statements_on_source_id"
    t.index ["webpage_id"], name: "index_statements_on_webpage_id"
  end

  create_table "webpages", force: :cascade do |t|
    t.string "url"
    t.string "language"
    t.string "rdf_uri"
    t.bigint "rdfs_class_id"
    t.bigint "website_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.datetime "archive_date", precision: nil
    t.bigint "jsonld_output_id"
    t.bigint "discovery_target_website_id"
    t.boolean "resource_list_identity_pending", default: false, null: false
    t.datetime "resource_list_refresh_requested_at"
    t.datetime "resource_list_refreshed_at"
    t.string "resource_list_extraction_digest"
    t.jsonb "resource_list_fetch_evidence", default: {}, null: false
    t.boolean "virtual_canonical_identity_pending", default: false, null: false
    t.bigint "virtual_replaced_by_id"
    t.index ["discovery_target_website_id"], name: "index_webpages_on_discovery_target_website_id"
    t.index ["jsonld_output_id"], name: "index_webpages_on_jsonld_output_id"
    t.index ["rdfs_class_id"], name: "index_webpages_on_rdfs_class_id"
    t.index ["url", "website_id"], name: "index_webpages_on_url_and_website_id", unique: true
    t.index ["url"], name: "index_webpages_on_url"
    t.index ["website_id"], name: "index_webpages_on_website_id"
    t.index ["virtual_replaced_by_id"], name: "webpages_virtual_replaced_by"
  end

  create_table "websites", force: :cascade do |t|
    t.string "name"
    t.string "seedurl"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "graph_name", default: "http://artsdata.ca"
    t.string "default_language", default: "en"
    t.integer "schedule_every_days"
    t.datetime "last_refresh", precision: nil
    t.time "schedule_time"
    t.string "province"
    t.string "city"
    t.boolean "monitorable"
    t.string "distillator_mode", default: "legacy", null: false
    t.string "pairing_verification_mode", default: "fast", null: false
    t.datetime "transition_check_requested_at"
    t.boolean "preferred", default: false, null: false
    t.bigint "test_copy_of_website_id"
    t.jsonb "resource_list_refresh_plan", default: {}, null: false
    t.boolean "auto_pair_events", default: false, null: false
    t.boolean "exclude_past_events", default: false, null: false
    t.index "lower((seedurl)::text)", name: "index_websites_on_lower_seedurl_unique", unique: true
    t.string "fetch_pacing_mode", default: "off", null: false
    t.integer "fetch_pacing_min_delay_ms"
    t.string "operational_status", default: "active", null: false
    t.integer "business_importance", default: 0, null: false
    t.index ["distillator_mode"], name: "index_websites_on_distillator_mode"
    t.index ["test_copy_of_website_id"], name: "index_websites_on_test_copy_of_website_id"
    t.index ["transition_check_requested_at"], name: "index_websites_on_transition_check_requested_at"
    t.check_constraint "business_importance >= 0 AND business_importance <= 99", name: "website_business_importance_range"
    t.check_constraint "operational_status::text = ANY (ARRAY['active'::character varying, 'inactive'::character varying]::text[])", name: "website_operational_status_allowed"
    t.check_constraint "pairing_verification_mode::text = ANY (ARRAY['fast'::character varying::text, 'strict'::character varying::text])", name: "website_pairing_verification_mode_allowed"
  end

  add_foreign_key "distillator_acquisition_executions", "distillator_acquisition_receipts", column: "acquisition_receipt_id", on_delete: :nullify
  add_foreign_key "distillator_acquisition_executions", "distillator_refresh_cycles", column: "refresh_cycle_id", on_delete: :nullify
  add_foreign_key "distillator_acquisition_receipts", "distillator_refresh_cycles", column: "refresh_cycle_id", on_delete: :nullify
  add_foreign_key "distillator_fetch_attempts", "distillator_fetch_host_profiles", column: "profile_id"
  add_foreign_key "distillator_fetch_host_sites", "distillator_fetch_host_profiles", column: "profile_id"
  add_foreign_key "distillator_fetch_host_sites", "websites"
  add_foreign_key "distillator_migration_baselines", "websites", on_delete: :cascade
  add_foreign_key "distillator_publications", "distillator_refresh_cycles", column: "refresh_cycle_id", on_delete: :nullify
  add_foreign_key "distillator_publications", "websites", on_delete: :nullify
  add_foreign_key "distillator_refresh_cycles", "websites"
  add_foreign_key "distillator_refresh_tasks", "distillator_refresh_cycles", column: "cycle_id"
  add_foreign_key "distillator_rollout_events", "websites"
  add_foreign_key "distillator_site_transitions", "distillator_transition_batches", column: "batch_id"
  add_foreign_key "distillator_site_transitions", "distillator_transition_runs", column: "post_run_id", on_delete: :nullify
  add_foreign_key "distillator_site_transitions", "distillator_transition_runs", column: "pre_run_id", on_delete: :nullify
  add_foreign_key "distillator_site_transitions", "websites", on_delete: :nullify
  add_foreign_key "distillator_transition_checkpoints", "distillator_transition_runs", column: "transition_run_id", on_delete: :cascade
  add_foreign_key "distillator_transition_evidence", "distillator_transition_runs", column: "transition_run_id"
  add_foreign_key "distillator_transition_evidence", "websites"
  add_foreign_key "distillator_transition_exclusions", "distillator_transition_runs", column: "source_run_id"
  add_foreign_key "distillator_transition_exclusions", "websites"
  add_foreign_key "distillator_transition_runs", "websites"
  add_foreign_key "distillator_virtual_document_bodies", "distillator_virtual_document_collections", column: "collection_id", on_delete: :cascade
  add_foreign_key "distillator_virtual_document_collections", "webpages", column: "resource_list_id", on_delete: :cascade
  add_foreign_key "distillator_virtual_document_collections", "websites", on_delete: :cascade
  add_foreign_key "distillator_virtual_document_generations", "distillator_virtual_document_collections", column: "collection_id", on_delete: :cascade
  add_foreign_key "distillator_virtual_event_identities", "distillator_virtual_document_collections", column: "collection_id", on_delete: :cascade
  add_foreign_key "distillator_virtual_event_identities", "webpages", on_delete: :nullify
  add_foreign_key "distillator_virtual_event_identities", "webpages", column: "legacy_webpage_id", on_delete: :nullify
  add_foreign_key "distillator_virtual_event_identities", "websites", on_delete: :cascade
  add_foreign_key "dsl_library_versions", "dsl_library_entries"
  add_foreign_key "entity_review_operations", "statements", on_delete: :nullify
  add_foreign_key "entity_review_operations", "websites", on_delete: :nullify
  add_foreign_key "event_lifecycle_decisions", "event_lifecycle_runs", on_delete: :cascade
  add_foreign_key "event_lifecycle_decisions", "webpages", on_delete: :nullify
  add_foreign_key "event_lifecycle_runs", "websites", on_delete: :cascade
  add_foreign_key "event_review_assessments", "statements", on_delete: :nullify
  add_foreign_key "event_review_assessments", "websites", on_delete: :nullify
  add_foreign_key "health_baselines", "websites", on_delete: :cascade
  add_foreign_key "health_diagnostic_runs", "webpages", on_delete: :cascade
  add_foreign_key "health_diagnostic_runs", "websites", on_delete: :cascade
  add_foreign_key "health_portfolio_report_items", "health_portfolio_reports", on_delete: :cascade
  add_foreign_key "health_priority_adjustments", "websites", on_delete: :cascade
  add_foreign_key "health_source_checkpoints", "websites", on_delete: :cascade
  add_foreign_key "messages", "distillator_publications", column: "publication_id"
  add_foreign_key "pairing_review_decisions", "websites"
  add_foreign_key "pairing_verification_runs", "websites"
  add_foreign_key "preprocessing_runs", "preprocessing_policies"
  add_foreign_key "properties", "rdfs_classes"
  add_foreign_key "resource_list_date_evidences", "websites"
  add_foreign_key "resource_list_historical_checks", "webpages"
  add_foreign_key "resource_list_historical_checks", "websites"
  add_foreign_key "resource_list_exclusions", "websites"
  add_foreign_key "resource_list_monitoring_states", "webpages", on_delete: :cascade
  add_foreign_key "resource_list_monitoring_states", "websites", on_delete: :cascade
  add_foreign_key "resource_list_refresh_runs", "websites"
  add_foreign_key "resource_list_test_runs", "websites"
  add_foreign_key "search_exceptions", "rdfs_classes"
  add_foreign_key "sources", "properties"
  add_foreign_key "sources", "websites"
  add_foreign_key "statements", "sources"
  add_foreign_key "statements", "webpages"
  add_foreign_key "webpages", "jsonld_outputs"
  add_foreign_key "webpages", "rdfs_classes"
  add_foreign_key "webpages", "webpages", column: "virtual_replaced_by_id", on_delete: :nullify
  add_foreign_key "webpages", "websites"
  add_foreign_key "webpages", "websites", column: "discovery_target_website_id"
  add_foreign_key "websites", "websites", column: "test_copy_of_website_id"
end
