# frozen_string_literal: true

require "json"

module ResourceLists
  # On-demand, non-persisting diagnostic of a candidate bilingual pairing.
  # Executes exactly one existing selected Dates DSL for the requested Event
  # Webpage. Does not call refresh_statement_helper or save a Statement.
  # No inference from a URI key or list position is accepted as a match.
  class IndependentDateCheck
    Invalid = Class.new(StandardError)
    Result = Struct.new(:status, :language, :event_url, :source_id, :reference_url,
      :reference_statement_id, :date_count, :date_display, :reference_date_display,
      :message, keyword_init: true)
    MAX_DATES = 100

    def self.call(website:, event_url:, language:)
      new(website: website, event_url: event_url, language: language).call
    end

    def initialize(website:, event_url:, language:)
      @website, @event_url, @language = website, event_url.to_s, language.to_s
    end

    def call
      raise Invalid, "Unsupported language" unless %w[en fr].include?(@language)
      page = @website.webpages.event_pages.find_by!(url: @event_url, language: @language)
      raise Invalid, "Event page missing RDF identity" if page.rdf_uri.blank?
      owners = @website.webpages.event_pages.where(rdf_uri: page.rdf_uri).to_a
      raise Invalid, "A unique EN/FR existing identity is required" unless
        owners.size == 2 && owners.map(&:language).sort == %w[en fr]
      other = owners.find { |owner| owner.id != page.id }
      reference = SavedEventDates.for_webpages(website: @website, webpages: [[other.id, other.url]])[other.url]
      raise Invalid, "The counterpart has no directly saved Date evidence" unless reference

      # Match the selected source resolution for this language. Do not use a
      # French-only source to claim an independent English extraction.
      sources = Source.joins(:property).where(website_id: @website.id,
        language: [@language, ""], selected: true,
        properties: { rdfs_class_id: page.rdfs_class_id, label: "Dates" }).to_a
      exact = sources.select { |source| source.language == @language }
      eligible = exact.any? ? exact : sources.select { |source| source.language.blank? }
      raise Invalid, "No selected #{@language.upcase} Dates DSL is configured" unless eligible.one?
      source = eligible.first
      raise Invalid, "POST-based Dates DSL is not eligible for read-only verification" if source.json_post?
      raise Invalid, "Manual Dates sources cannot be independently extracted" if source.algorithm_value.to_s.blank? ||
        source.algorithm_value.to_s.split(";").any? { |step| step.strip.start_with?("manual=") }

      # The existing DSL may fetch according to its standard cache policy.
      # No Statement is instantiated or written, and result is strictly ephemeral.
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      raw = helper.run_dsl(algorithm: source.algorithm_value, render_js: source.render_js,
        language: source.language, url: page.url, scrape_options: {
          website: @website, website_id: @website.id, mode: :internal
        })
      return outcome("inconclusive", page, source, other, reference, nil, "Dates extraction aborted") if
        raw.is_a?(Array) && raw.first == "abort_update"
      formatted = helper.format_datatype(raw, source.property, page)
      parsed = SavedEventDates.parse(JSON.generate(formatted))
      return outcome("inconclusive", page, source, other, reference, nil, "No usable ISO dates were extracted") unless
        parsed && parsed[:date_values].size <= MAX_DATES

      # Compare *complete* date sets, not only the first date used in sorting.
      status = parsed.fetch(:date_values) == reference.fetch(:date_values) ? "agree" : "disagree"
      message = status == "agree" ? "Independent dates agree with the saved counterpart Dates Statement" :
        "Independent dates differ; review schedule/zone/source currency before accepting this pairing"
      outcome(status, page, source, other, reference, parsed, message)
    rescue ActiveRecord::RecordNotFound
      raise Invalid, "The selected Event Webpage is no longer available"
    end

    private

    def outcome(status, page, source, other, reference, parsed, message)
      Result.new(status: status, language: @language, event_url: page.url, source_id: source.id,
        reference_url: other.url, reference_statement_id: reference[:date_statement_id],
        date_count: parsed&.dig(:date_count), date_display: parsed&.dig(:date_display),
        reference_date_display: reference[:date_display], message: message)
    end
  end
end
