class EntityExternalIdentifier < ApplicationRecord
  validates :provider, :value, :resource_uri, presence: true
end
