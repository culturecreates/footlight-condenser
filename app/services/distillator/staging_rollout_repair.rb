module Distillator
  class StagingRolloutRepair
    WebsiteSummary = Struct.new(:id, :name, :seedurl, :mode, keyword_init: true)

    Result = Struct.new(
      :dry_run,
      :applied,
      :invalid_count,
      :inspected_count,
      :excluded_counts,
      :repaired_count,
      :websites,
      :changed_websites,
      :unchanged_websites,
      :errors,
      keyword_init: true
    ) do
      def success?
        errors.blank?
      end
    end

    def self.call(...)
      new(...).call
    end

    def initialize(apply: false, actor: "staging_rollout_repair", reason: "Staging rollout repair")
      @apply = apply
      @actor = actor
      @reason = reason
    end

    def call
      @inventory = Distillator::TransitionRuntime.staging_rollout_inventory
      invalid_websites = @inventory.fetch(:invalid)
      summaries = invalid_websites.map { |website| website_summary(website) }

      return dry_run_result(summaries) unless apply?
      return failure_result(summaries, "Staging rollout repair can only run on staging.") unless Distillator::TransitionRuntime.staging?

      repaired_count = 0
      errors = []
      changed_websites = []
      unchanged_websites = []

      invalid_websites.each do |website|
        website.with_lock do
          # Recheck current eligibility and mode under the same row lock as the
          # transition. A stale preview must not change a now-excluded Website.
          unless Health::PortfolioScope.eligible?(website) && Distillator::TransitionRuntime.staging_rollout_mode_invalid?(website.distillator_mode)
            errors << "#{website.id} #{website.name}: eligibility or mode changed; inspect again"
            unchanged_websites << website_summary(website)
            next
          end
          result = Distillator::RolloutTransition.call(
            website: website,
            to_mode: "shadow",
            actor: actor,
            reason: reason
          )

          if result.success?
            repaired_count += 1
            changed_websites << website_summary(website.reload)
          else
            errors << "#{website.id} #{website.name}: #{result.errors.join(', ')}"
            unchanged_websites << website_summary(website)
          end
        end
      end

      Result.new(
        dry_run: false,
        applied: true,
        invalid_count: summaries.length,
        inspected_count: @inventory.fetch(:inspected).size,
        excluded_counts: @inventory.fetch(:excluded_counts),
        repaired_count: repaired_count,
        websites: summaries,
        changed_websites: changed_websites,
        unchanged_websites: unchanged_websites,
        errors: errors
      )
    end

    private

    attr_reader :actor, :reason

    def apply?
      @apply == true
    end

    def website_summary(website)
      WebsiteSummary.new(
        id: website.id,
        name: website.name,
        seedurl: website.seedurl,
        mode: website.distillator_mode.presence || "blank"
      )
    end

    def dry_run_result(summaries)
      Result.new(
        dry_run: true,
        applied: false,
        invalid_count: summaries.length,
        inspected_count: @inventory.fetch(:inspected).size,
        excluded_counts: @inventory.fetch(:excluded_counts),
        repaired_count: 0,
        websites: summaries,
        changed_websites: [],
        unchanged_websites: summaries,
        errors: []
      )
    end

    def failure_result(summaries, error)
      Result.new(
        dry_run: false,
        applied: false,
        invalid_count: summaries.length,
        inspected_count: @inventory.fetch(:inspected).size,
        excluded_counts: @inventory.fetch(:excluded_counts),
        repaired_count: 0,
        websites: summaries,
        changed_websites: [],
        unchanged_websites: summaries,
        errors: [error]
      )
    end
  end
end
