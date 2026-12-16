# frozen_string_literal: true

if Rails.env.development?
  require Rails.root.join("lib/development_build_identity").to_s
  Rails.application.config.x.development_build_identity = DevelopmentBuildIdentity.capture(Rails.root)
end
