# Syncs a family again some hours after the SimpleFIN bridge was still
# collecting the bank data (Provider::Simplefin's :not_ready), which can last
# longer than one sync may wait. Without it, the next try is a day later.
class SimplefinNotReadyRetryJob < ApplicationJob
  queue_as :scheduled

  # The wait after the first and after the second failure in a row. After a
  # third one the daily sync takes over: each try costs several requests of
  # the bridge's daily quota.
  WAITS = [ 1.hour, 3.hours ].freeze
  # Older failures belong to an earlier day and do not count.
  STREAK_WINDOW = 12.hours

  # The streak is read from the syncs rather than passed from job to job, so
  # the daily sync and one started by a page visit share the same limit.
  def self.schedule_after(sync)
    item = sync.syncable
    last_success = item.syncs.completed.maximum(:created_at)
    failures = item.syncs.failed.where(created_at: STREAK_WINDOW.ago..sync.created_at).where.not(id: sync.id)
    failures = failures.where("syncs.created_at > ?", last_success) if last_success

    wait = WAITS[failures.count]
    set(wait: wait).perform_later(item, sync) if wait
  end

  # The whole family, because rules and transfer matches run only after a
  # family sync.
  def perform(simplefin_item, failed_sync)
    return if simplefin_item.scheduled_for_deletion? || simplefin_item.requires_update?
    # Someone else tried again since: a success leaves nothing to do, and a
    # failure planned its own next try.
    return if simplefin_item.syncs.where("syncs.created_at > ?", failed_sync.created_at).exists?

    simplefin_item.family.sync_later
  end
end
