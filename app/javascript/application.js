// Entry point for the build script in your package.json
import ujs from "@rails/ujs";
ujs.start();
// import "@hotwired/turbo-rails"; // Disabled Turbo for the entire website
import consumer from "./channels/cable";
import "./statements_show";
import "./statement_editor";
import "./dsl_preview";
import "./source_dirty_state";
import "./source_comparison";
import "./source_class_filter";
import "./source_page_preview";
import "./operator_context_card";
import "./transition_checks";
import "./transition_exclusions";
import "./website_index";
import "./pairing_section_state";
import "./resource_list_polling";
import "./health_table_sort";
import "./table_density";
import "./event_reviews";
import "./transition_workflows";
import "./wringer_reachability";
import "./navigation/header";

import "./health_map";
