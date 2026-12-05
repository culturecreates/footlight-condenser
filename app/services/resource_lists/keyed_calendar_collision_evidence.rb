# frozen_string_literal: true

module ResourceLists
  # Diagnostic only. Retain every key/URL observation (and its page) rather
  # than accepting the arbitrary first or last URL for a duplicated key.
  # Does not modify KeyedCalendarAlignment or authorize any pairing/import.
  class KeyedCalendarCollisionEvidence
    def self.call(pages:)
      rows = pages.flat_map do |(language, page_number), capture|
        next [] unless capture.fetch(:status) == "observed"
        capture.fetch(:cards).map do |card|
          { language: language.to_s, page: page_number, key: card.fetch(:key), url: card.fetch(:url) }
        end
      end
      key_collisions = rows.group_by { |row| [row[:language], row[:key]] }.filter_map do |(language, key), records|
        urls = records.map { |row| row[:url] }.uniq
        { kind: "key_maps_to_multiple_urls", language: language, key: key, urls: urls.sort,
          entries: records } if urls.size > 1
      end
      url_collisions = rows.group_by { |row| [row[:language], row[:url]] }.filter_map do |(language, url), records|
        keys = records.map { |row| row[:key] }.uniq
        { kind: "url_maps_to_multiple_keys", language: language, url: url, keys: keys.sort,
          entries: records } if keys.size > 1
      end
      unsafe_keys = (key_collisions.map { |entry| entry[:key] } +
        url_collisions.flat_map { |entry| entry[:keys] }).uniq.sort
      { key_collisions: key_collisions, url_collisions: url_collisions,
        unsafe_keys: unsafe_keys, observed_cards_by_language: rows.group_by { |row| row[:language] }.transform_values(&:size),
        note: "Shared image keys cannot identify individual events without independent discriminating evidence." }
    end
  end
end
