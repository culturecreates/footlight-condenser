module Distillator
  module Pacing
    class Maintenance
      def self.call
        FetchAttempt.where.not(status: "running").where("finished_at < ?", 7.days.ago).in_batches.delete_all
        FetchPacingReceipt.where("completed_at < ?", 1.day.ago).in_batches.delete_all
        FetchDeferredJob.where(status: "completed").where("updated_at < ?", 7.days.ago).in_batches.delete_all
        # Pending receipts retain their expiry marker until an operator restarts
        # the job. Removing them would silently reissue completed network steps.
      end
    end
  end
end
