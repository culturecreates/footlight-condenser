# frozen_string_literal: true

module EventReviews
  # Investigation prompts only: no HTTP, repair, suppression or automatic
  # certification. A generic page can be legitimate; the reviewer decides.
  class CaptureSignals
    def self.call(original_url:, final_url:, title:, text:, script_count: 0)
      flags = []
      heading = title.to_s.downcase
      sample = "#{heading} #{text.to_s.first(2500).downcase}"
      flags << 'Possible access challenge or denied page; HTTP 200 is insufficient.' if sample.match?(/access denied|verify.{0,30}human|cf-chl-|captcha|checking your browser|just a moment/)
      flags << 'Possible soft 404 or unavailable Event; verify visible publisher content.' if heading.match?(/not found|introuvable|404|page unavailable/) || text.to_s.first(250).match?(/page (?:not found|introuvable)/i)
      flags << 'Little captured visible content with scripts present; client rendering may be incomplete.' if text.to_s.strip.length < 120 && script_count.positive?
      if final_url.blank?
        flags << 'Final destination is not recorded; correct-page acquisition is unverified.'
      else
        original, final = URI.parse(original_url.to_s), URI.parse(final_url.to_s)
        if original.host != final.host
          flags << 'Recorded redirect changes host; verify this is the intended publisher Event.'
        elsif original.path != final.path && final.path.to_s.split('/').reject(&:empty?).size <= 1
          flags << 'Recorded redirect reaches a short landing path; verify Event-specific content.'
        end
      end
      flags
    rescue URI::InvalidURIError
      flags << 'Original or final URL cannot be interpreted; destination is unverified.'
    end
  end
end
