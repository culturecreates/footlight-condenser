class Message < ApplicationRecord
  belongs_to :publication, class_name: "Distillator::Publication", optional: true, inverse_of: :messages
end
