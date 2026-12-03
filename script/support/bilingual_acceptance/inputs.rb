# frozen_string_literal: true
require "digest"
require "json"
require "csv"
require "zlib"

module BilingualAcceptance
  class Inputs
    Missing = Class.new(StandardError)
    RDF = {
      "placedesarts-com" => { "sha256" => "ddf59b0c16f36cf2eedaee689a3ae3027eb67070ea3f82f5cc7ce357773332e4", "bytes" => 1_012_267, "roots" => 218 },
      "amphitheatrecogeco-com" => { "sha256" => "72addc63da0ee860f7c27eeef299089e4f54828a02c61d62bfa692d4f9dcb3ea", "bytes" => 455_928, "roots" => 98 }
    }.freeze
    CACHE_HASH = "93f50223a87bcaf6e1334e19e81fa9fb0b6c945eebd4fb73b192565de962bb71"
    DUMP_HASH = "7d604e113e2124785d2304c9fa73445e6c5f0a97f6adf5abaacfca765dd63ba1"
    CACHE_COLUMNS = %w[uri html http_response_code scrape_date successful_refresh].freeze
    attr_reader :directory, :manifest
    def initialize(directory:)
      @directory = File.realpath(directory)
      @manifest = {}
    end
    def verify!
      RDF.each { |site, expected| verify_file("#{site}.json", expected.fetch("sha256"), expected.fetch("bytes"), required: true) }
      verify_file("wringer-selected-cache.csv.gz", CACHE_HASH, nil, required: true)
      verify_file("condenser-staging.dump", DUMP_HASH, nil, required: false)
      verify_file("placedesarts-qa-local.dump", "f44b36cb655426bf5661b8980103b482362c2fcd7ece09e951570b526c798d5e", 162_231_692, required: false)
      verify_file("place_des_arts_sitemap_pair_candidates_2026-12-01.csv", "2b84badd7acda5bdaf94dbacf28e4e00ab7326e86678ca1a3118488395a1bec7", 376_509, required: false)
      self
    end
    def path(name) = File.join(directory, name)
    def dump_available? = manifest.dig("condenser-staging.dump", "status") == "PASS"
    def graph(site) = JSON.parse(File.binread(path("#{site}.json")))
    def each_cache
      return enum_for(:each_cache) unless block_given?
      Zlib::GzipReader.open(path("wringer-selected-cache.csv.gz")) do |io|
        csv = CSV.new(io, headers: true, field_size_limit: 128 * 1024 * 1024)
        row = csv.shift
        raise ArgumentError, "Unexpected cache CSV columns" unless csv.headers == CACHE_COLUMNS
        while row
          yield row.to_h
          row = csv.shift
        end
      end
    end
    private
    def verify_file(name, digest, bytes, required:)
      file = path(name)
      unless File.file?(file)
        manifest[name] = { "status" => "INCONCLUSIVE", "reason" => "input_missing", "expected_sha256" => digest }
        raise Missing, "Required input missing: #{name}" if required
        return
      end
      raise ArgumentError, "Refusing symlinked input: #{name}" if File.symlink?(file)
      actual = Digest::SHA256.file(file).hexdigest
      size = File.size(file)
      raise ArgumentError, "Input checksum/size mismatch: #{name}" unless actual == digest && (!bytes || size == bytes)
      manifest[name] = { "status" => "PASS", "sha256" => actual, "bytes" => size }
    end
  end
end
