require "test_helper"

class SimplefinNotReadyRetryJobTest < ActiveJob::TestCase
  setup do
    @family = families(:dylan_family)
    @item = @family.simplefin_items.create!(name: "SimpleFIN", access_url: "https://example.com/access")
    @item.simplefin_accounts.create!(
      name: "Checking", account_id: "sf_1", account_type: "checking", currency: "USD", current_balance: 1,
      account: accounts(:depository)
    )
  end

  test "a sync that finds the bridge not ready plans another one an hour later" do
    freeze_time do
      sync = failed_sync(:not_ready)

      assert_predicate sync, :failed?
      assert_enqueued_with(job: SimplefinNotReadyRetryJob, args: [ @item, sync ], at: 1.hour.from_now)
    end
  end

  test "another error plans no retry" do
    assert_no_enqueued_jobs(only: SimplefinNotReadyRetryJob) { failed_sync(:rate_limited) }
  end

  test "waits longer after the second failure in a row and stops after the third" do
    failed_sync(:not_ready)
    travel 1.hour

    freeze_time do
      second = failed_sync(:not_ready)
      assert_enqueued_with(job: SimplefinNotReadyRetryJob, args: [ @item, second ], at: 3.hours.from_now)
    end

    travel 3.hours
    assert_no_enqueued_jobs(only: SimplefinNotReadyRetryJob) { failed_sync(:not_ready) }
  end

  test "failures before a good sync or of an earlier day do not count" do
    2.times { failed_sync(:not_ready) }
    travel 1.minute
    @item.syncs.create!(status: "completed")
    travel 1.minute
    assert_enqueued_jobs(1, only: SimplefinNotReadyRetryJob) { failed_sync(:not_ready) }

    travel 1.day
    assert_enqueued_jobs(1, only: SimplefinNotReadyRetryJob) { failed_sync(:not_ready) }
  end

  test "syncs the family, so that its rules run too" do
    sync = @item.syncs.create!(status: "failed")

    assert_difference "@family.syncs.count", 1 do
      SimplefinNotReadyRetryJob.perform_now(@item, sync)
    end
  end

  test "does nothing when the connection was synced again since the failure" do
    sync = @item.syncs.create!(status: "failed", created_at: 1.hour.ago)
    @item.syncs.create!(status: "completed")

    assert_no_difference "Sync.count" do
      SimplefinNotReadyRetryJob.perform_now(@item, sync)
    end
  end

  test "does nothing when the connection needs a new token" do
    sync = @item.syncs.create!(status: "failed")
    @item.update!(status: :requires_update)

    assert_no_difference "Sync.count" do
      SimplefinNotReadyRetryJob.perform_now(@item, sync)
    end
  end

  private
    def failed_sync(error_type)
      SimplefinItem::Importer.any_instance.stubs(:import)
        .raises(Provider::Simplefin::SimplefinError.new("no data", error_type))

      @item.syncs.create!.tap(&:perform)
    end
end
