# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
Rails.application.config.filter_parameters += [:password, :api_key, :google_maps_api, :google_places_api_key, :session_token, :google_content]
Rails.application.config.filter_parameters += [:evidence_tokens]
